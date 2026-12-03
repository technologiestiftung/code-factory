![](https://img.shields.io/badge/Built%20with%20%E2%9D%A4%EF%B8%8F-at%20Technologiestiftung%20Berlin-blue)

<!-- ALL-CONTRIBUTORS-BADGE:START - Do not remove or modify this section -->

[![All Contributors](https://img.shields.io/badge/all_contributors-0-orange.svg?style=flat-square)](#contributors-)

<!-- ALL-CONTRIBUTORS-BADGE:END -->

# code-factory

Shared tooling to let Claude work on the repos of Technologiestiftung Berlin.

- [`claude-runner/`](claude-runner): self-hosted runner on a Mac. Every Claude job gets a fresh Ubuntu VM, cloned from a golden image of its repo. Optional: `@claude` in Asana tasks.
- [`.github/workflows/`](.github/workflows): reusable workflows `claude.yml` (`@claude` in issues and PRs) and `claude-asana.yml` (`@claude` in Asana). Repos call them; they don't copy them.
- [`templates/`](templates): what a repo needs to call them.

Claude never merges. It opens PRs, and a human reviews them.

## Use the code factory in a new repo

Requirements: the repo is in the `technologiestiftung` org and public (private repos are not supported yet).

### 1. Org (admin)

- Runner group (Org settings → Actions → Runner groups): give it access to the repo.
- Runner GitHub App: give its installation access to the repo.
- Install the [Claude GitHub App](https://github.com/apps/claude) on the repo.

### 2. Runner host

Add the repo to `repos` in the host config (1Password, see [Config](claude-runner/README.md#config)):

```json
{ "repo": "technologiestiftung/my-repo", "branch": "main" }
```

`branch` is the branch the golden image is built from. If the repo has a `.claude-runner/setup.sh` (step 3), merge it into that branch first. The `runs-on` label defaults to `claude-my-repo`. Then, on the host:

```sh
cd claude-runner
./pull-config.sh
./build-golden.sh my-repo   # ~20 min
./install.sh
```

### 3. Repo

1. Copy the caller workflow and edit every line marked `CHANGE` (details in [`templates/README.md`](templates/README.md)):
   ```sh
   mkdir -p .github/workflows
   cp <code-factory>/templates/.github/workflows/claude.yml .github/workflows/
   ```
   - Pin `uses: technologiestiftung/code-factory/.github/workflows/claude.yml@<sha>` to a commit on code-factory's `main`.
   - Set `runner-label`, `base-branch` and `allowed-tools`.
2. Create the environment `claude` (Settings → Environments). Deployment branches: the default branch and `refs/pull/*/merge`. Secret: `ANTHROPIC_API_KEY`.
3. Optional: add `.claude-runner/setup.sh` (runs once per image build, e.g. install dependencies) and `.claude-runner/restore.sh` (runs at the start of each job, e.g. reuse `node_modules`). Node example: [`templates/.claude-runner/`](templates/.claude-runner). Without them, jobs get the base image: git, gh, Docker, Bun, Claude Code.
4. Merge, then write `@claude` in an issue. Only org members and collaborators can trigger it.

### 4. Optional: Asana

1. Host config: map the board to the repo in `asana.boards` and make sure the users are in `asana.users`. Add the bot user to the board.
2. Create the repo's encryption key in the keychain and as secret `ASANA_CONTEXT_KEY` in its `claude` environment ([Asana setup](claude-runner/README.md#asana), step 3).
3. Copy `templates/.github/workflows/claude-asana.yml` into the repo, edit the `CHANGE` lines, and merge it into the default branch.
4. Re-run `./install.sh` on the host, then @-mention the bot user in a task on that board.

### Keep it up to date

Callers pin a code-factory commit. To update, bump the SHA in a reviewed PR (e.g. with Renovate). The runner host should check out the same commit.

## Contributing

Before you create a pull request, write an issue so we can discuss your changes.

## Contributors

Thanks goes to these wonderful people ([emoji key](https://allcontributors.org/docs/en/emoji-key)):

<!-- ALL-CONTRIBUTORS-LIST:START - Do not remove or modify this section -->
<!-- prettier-ignore-start -->
<!-- markdownlint-disable -->
<table>
  <tr>
  </tr>
</table>

<!-- markdownlint-restore -->
<!-- prettier-ignore-end -->

<!-- ALL-CONTRIBUTORS-LIST:END -->

This project follows the [all-contributors](https://github.com/all-contributors/all-contributors) specification. Contributions of any kind welcome!

## Content Licensing

Texts and content available as [CC BY](https://creativecommons.org/licenses/by/3.0/de/).

Illustrations by {MARIA_MUSTERFRAU}, all rights reserved.

## Credits

<table>
  <tr>
    <td>
      Made by <a href="https://citylab-berlin.org/de/start/">
        <br />
        <br />
        <img width="140" src="https://logos.citylab-berlin.org/logo-citylab-color.svg" alt="Link to the CityLAB Berlin website" />
      </a>
    </td>
    <td>
      A project by <a href="https://www.technologiestiftung-berlin.de/">
        <br />
        <br />
        <img width="150" src="https://logos.citylab-berlin.org/logo-technologiestiftung-berlin-de.svg" alt="Link to the Technologiestiftung Berlin website" />
      </a>
    </td>
    <td>
      Supported by <a href="https://www.berlin.de/rbmskzl/">
        <br />
        <br />
        <img width="80" src="https://logos.citylab-berlin.org/logo-berlin-senatskanzelei-de.svg" alt="Link to the Senate Chancellery of Berlin"/>
      </a>
    </td>
  </tr>
</table>

## Related Projects
