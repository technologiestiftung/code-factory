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
- `runs-on`: your runner label (`RUNNER_LABELS` in `claude-runner/config.sh`).
- `allowed_bots` (Asana only): your runner GitHub App slug plus `[bot]`.
- `--allowedTools`: the tools your repo needs.
- The install step: drop it if the repo has no `package-lock.json`.

Then, in the repo:

1. Create the environment `claude`. Allow the deployment branches `main` (default branch) and `refs/pull/*/merge` (PR review comments). Add the secret `ANTHROPIC_API_KEY`.
2. Asana only: add the secret `ASANA_CONTEXT_KEY` to `claude`. Merge `claude-asana.yml` into the default branch.
3. Give the runner group access to the repo.

## Limits

The golden image warms one repo (`REPO` and `golden/provision.sh` in `claude-runner`). Today that is BärGPT. Other repos still run, but without warm `node_modules` and with BärGPT's tools in the image.
