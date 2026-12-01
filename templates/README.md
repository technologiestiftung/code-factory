# Workflow templates

Copy these files into a repo to run Claude on the [claude-runner](../claude-runner) Tart VMs.

| File | Purpose |
|---|---|
| `.github/workflows/claude.yml` | `@claude` in GitHub issues, PRs and reviews |
| `.github/workflows/claude-asana.yml` | `@claude` in Asana, dispatched by `asana-listener.mts` (optional) |
| `.github/actions/warm-node-modules/action.yml` | Reuses the golden image's `node_modules` when the lockfile matches |
| `.github/scripts/claude-usage.mts` | Adds duration, tokens and cost to Claude's reply |

## Use

```sh
cp -R templates/.github /path/to/your-repo/
grep -rn "CHANGE" /path/to/your-repo/.github
```

Edit every line marked `CHANGE`:

- `BASE_BRANCH`: the branch Claude opens PRs against.
- `runs-on`: the repo's runner label, `claude-<name>` or `RUNNER_LABEL` in `claude-runner/repos/<name>/repo.conf`.
- `allowed_bots` (Asana only): your runner GitHub App slug plus `[bot]`.
- `--allowedTools`: the tools your repo needs.
- The install step: drop it if the repo has no `package-lock.json`.

Then, in the repo:

1. Create the environment `claude`. Allow the deployment branches `main` (default branch) and `refs/pull/*/merge` (PR review comments). Add the secret `ANTHROPIC_API_KEY`.
2. Asana only: add the secret `ASANA_CONTEXT_KEY` to `claude`. Merge `claude-asana.yml` into the default branch.
3. Add the repo to the runner: see "Add a repo" in [`claude-runner/README.md`](../claude-runner/README.md).

## Limits

Each repo gets its own golden image, so the repo must be added to `claude-runner/repos/` first. For now this only works for public repos.
