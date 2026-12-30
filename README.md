# lilbee engine packs

Engine packs for [lilbee](https://github.com/tobocop2/lilbee): llama.cpp, mistral.rs, text-embeddings-inference, ik_llama.cpp, mlx, OpenVINO Model Server and Lemonade.
Each release of this repository is one batch of pack archives (`.tar.gz`, or `.zip` for Windows). A batch has its own tag. The publish job creates it as a draft, adds `engine-manifest.json` and publishes it. Nothing edits a published release of packs. The one release that runs do edit is `compiler-cache`, which holds no pack.

## Build a batch

1. The list of packs is `engines/cells.yml` of `tobocop2/lilbee`, and the version pins are its `engine-pins.json`. This repository holds no copy. The input `lilbee_ref` names the lilbee tag or commit that a run reads them from, and builds with. The default is `main`, which the run resolves once to a full commit. The run fails if the ref does not exist. For a commit that is not on `main`, give the full commit. `make` reads the same value from `LILBEE_REF_INPUT`.
2. Run the `Build and publish engine packs` workflow. Pick an engine and give the batch a `tag_suffix` that no earlier tag has. The choice `all` selects every engine of the list.
3. The plan skips each cell whose archive a release already ships, so a run builds only the new cells. To build a published cell again, raise its build number in `engines/cells.yml` of lilbee.
4. The plan screens the licence that each cell declares with lilbee's own install check. If lilbee would refuse a cell, the run fails before any build starts.
5. The workflow builds each pack and checks it as `lilbee engine install` does. Then it creates the draft release with the `GITHUB_TOKEN` of this repository. No other token or secret exists. Set `prerelease` to create the release as a prerelease in the same call.
6. The publish job then writes `engine-manifest.json` onto the draft, with `tools/write_pack_manifest.py` of lilbee, and publishes the release. If the job fails after it created the draft, delete the draft and use "Re-run failed jobs": it takes the same artifacts, with no new build, while the run keeps them.

### Start one build by hand

Open the `Build and publish engine packs` workflow on the Actions page and use "Run workflow", or run this command:

```bash
gh workflow run build-packs.yml --repo tobocop2/lilbee-engine-packs -f engine=tei -f lilbee_ref=<tag or commit> -f tag_suffix=tei-<suffix>
```

`engine` selects the engine. `lilbee_ref` is the lilbee tag or commit to build from; leave it out to build from `main`. `tag_suffix` must be one that no earlier tag has.

## Compiler cache

The Linux llama.cpp, ik_llama.cpp and text-embeddings-inference builds use sccache, so a second build of the same source takes its objects from a cache. The cache of each cell is one asset of the prerelease `compiler-cache` (`<cell>.tar`, at most 2000 MiB of objects). It does not expire.

A build reads the cache and never needs it. If the asset is missing or is not a whole archive, the log says `compiler cache: none` and the build compiles every object. sccache finds an object by a hash of the compiler, its arguments and its inputs, not of the commit or the build image. So a later commit or a new build image uses an object again when those do not change.

Only a run of this repository's `main` branch that builds a commit of lilbee `main` writes the cache, and only from a build that succeeded. The job "Keep the compiler cache" uploads it and runs no build. That job and the publish job are the jobs with write access to releases. Everyone with write access to this repository can also change the release by hand.

When a cache is at 90 % of its limit or more, the run shows a warning. Above the limit, sccache removes old objects, and a later build compiles them again.

Objects stay in the cache after a pin goes back, until a person deletes the asset. To build a cell from nothing, delete its asset: `gh release delete-asset compiler-cache <cell>.tar --repo tobocop2/lilbee-engine-packs`.

Windows and macOS builds use no compiler cache.

## Publish the packs of an earlier run

Set `from_run` to the ID of an earlier `Build and publish engine packs` run, with `publish` on. No build job runs. The publish job downloads the packs of that run and takes them through the same checks. Set `engine` to select the engine.

Only a manual run of the default branch of this repository is taken. A run that failed or still runs is taken when each selected cell succeeded, for example after a failed publish job. The run is refused when it did not build each selected cell, when an artifact has expired (they stay 30 days), when a pack does not have the name that the plan gives now, when a pack names no lilbee commit, or when the list of packs, or a recipe or pin file of the engine, differs between the lilbee commit that built the packs and the ref of this publish. The release notes name the lilbee commit that built the packs.

The ref of a publish is `lilbee_ref`, else `main`. If `main` changed one of those files after the run, give the lilbee commit of the run as `lilbee_ref`.

From your computer: `make publish RUN=<id> ENGINE=<engine> SUFFIX=<suffix> LILBEE_REF_INPUT=<lilbee commit of the run>`.

## Build and publish without GitHub Actions

Log in once with `gh auth login`, with an account that has write access to this repository.

```bash
make release ENGINE=mistralrs
```

This builds each unpublished cell of the engine that your computer can build, runs the same checks as the workflow and publishes one release. It names each cell that needs another system. The next run ships those. `ENGINE=all` selects every engine.

The tag suffix is the engine name. For a second batch of an engine on one day, give another one: `make release ENGINE=llama SUFFIX=llama-mac`.

A stopped or failed run can start again: with `LILBEE_REF_INPUT` set to the commit of the first run, it does not build a cell that is already built in `dist/`. A failed cell publishes nothing. If the upload had started, the command names the draft release that it left. Check that no publish runs, then delete the draft and run the command again.

Run one publish at a time, and none while a workflow run publishes. GitHub does not stop two releases from holding the same file, so two publishes that run at the same time can both ship a pack. If that happens, delete one of the two releases (`gh release delete <tag> --cleanup-tag`) before the `engine-manifest` workflow of lilbee applies them.

### What each computer builds

| Computer | Builds | Install, besides git, gh, jq, yq, uv, make, bash and Python 3.12 |
|---|---|---|
| Linux x86_64 | llama, mistralrs, tei, ik, ovms, lemonade (Linux cells) | Docker (llama, ik, tei), `qemu-x86_64-static` (tei), cargo (mistralrs), binutils (llama, ik). lemonade needs Debian or Ubuntu. |
| macOS arm64 | llama Metal, mistralrs Metal, tei Metal, mlx | cmake (llama), cargo (mistralrs), rustup and Xcode (tei), zstd and the uv version of `engines/mlx.env` in lilbee (mlx) |
| Windows x86_64 (Git Bash) | llama, mistralrs, ovms, lemonade (Windows cells) | Visual Studio with the C++ tools (llama, mistralrs, ovms), cmake (llama), the CUDA toolkit for the CUDA cell, the Vulkan SDK for the Vulkan cell, cargo (mistralrs) |

No step of `make release` or `make publish` has run on Windows yet.

The command checks these before the first build. Builds use a lot of disk in `.work/` and `dist/`; delete both folders when the batch is published.

### Packs from several computers

1. On each computer, at the same commit of this repository, build with `make pack CELL=<id>`.
2. Copy each archive from `dist/<id>/`, with its `.sha256` and `.lilbee-commit` files, into one folder.
3. On one computer, run `make publish DIR=<folder> SUFFIX=<suffix>`. The folder holds each pack with its `.sha256` and `.lilbee-commit` files. Add `ENGINE=<engine>` to refuse a pack of another engine.

## Use a batch in lilbee

The `engine-manifest` workflow of lilbee applies the manifests each day and opens a pull request with the new pack list. To do it without the workflow, run this in a lilbee checkout and open a pull request with the changed files:

```bash
uv sync
uv run python tools/apply_pack_manifests.py
```
