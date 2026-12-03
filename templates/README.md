# Workflow templates

Copy these files into a repo to run Claude on the [claude-runner](../claude-runner) Tart VMs.

| File | Purpose |
|---|---|
| `.github/workflows/claude.yml` | `@claude` in GitHub issues, PRs and reviews |
| `.github/workflows/claude-asana.yml` | `@claude` in Asana, dispatched by `asana-listener.mts` (optional) |
| `.github/scripts/claude-thread-authors.mts` | Stops Claude on threads with text from outside the team (runs with Bun) |
| `.github/scripts/claude-usage.mts` | Adds duration, tokens and cost to Claude's reply (runs with Bun) |
| `.claude-runner/setup.sh` | Example (Node): builds the repo's golden image. Optional |
| `.claude-runner/restore.sh` | Example (Node): reuses the image's `node_modules` in each job. Optional |

## Use

```sh
cp -R templates/.github templates/.claude-runner /path/to/your-repo/
grep -rn "CHANGE" /path/to/your-repo/.github
```

Edit every line marked `CHANGE`:

- `BASE_BRANCH`: the branch Claude opens PRs against.
- `runs-on`: the repo's label in `RUNNER_REPOS` on the runner host (default `claude-<repo name>`).
- `allowed_bots` (Asana only): your runner GitHub App slug plus `[bot]`.
- `--allowedTools`: the tools your repo needs.
- `.claude-runner/`: adapt to what your jobs need, or delete it (base image only).

Then, in the repo:

1. Create the environment `claude`. Allow the deployment branches `main` (default branch) and `refs/pull/*/merge` (PR review comments). Add the secret `ANTHROPIC_API_KEY`.
2. Asana only: add the secret `ASANA_CONTEXT_KEY` to `claude`. Merge `claude-asana.yml` into the default branch.
3. Add the repo to the runner: see "Add a repo" in [`claude-runner/README.md`](../claude-runner/README.md).

## Limits

Each repo gets its own golden image, so the repo must be added to `RUNNER_REPOS` on the runner host first. For now this only works for public repos.
