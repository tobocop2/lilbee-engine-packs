# lilbee engine packs

Engine packs for [lilbee](https://github.com/tobocop2/lilbee): llama.cpp, mistral.rs, text-embeddings-inference, ik_llama.cpp, mlx, OpenVINO Model Server and Lemonade.
Each release of this repository is one batch of pack archives (`.tar.gz`, or `.zip` for Windows). A batch has its own tag. The publish job creates it as a draft, adds `engine-manifest.json` and publishes it. Nothing edits a published release.

## Build a batch

1. Set `LILBEE_REF` to a tag or a commit of `tobocop2/lilbee`. The build uses `tools/wheel-build`, the pack tooling and the engine pin files at that ref. A tag keeps its commit reachable. The run fails if the ref does not exist.
2. Run the `Build and publish engine packs` workflow. Pick an engine and give the batch a `tag_suffix` that no earlier tag has. The choice `all` selects every engine of `cells.yml`.
3. The plan skips each cell whose archive a release already ships, so a run builds only the new cells. To build a published cell again, raise its build number in `cells.yml`.
4. The plan screens the licence that each cell declares with lilbee's own install check. If lilbee would refuse a cell, the run fails before any build starts.
5. The workflow builds each pack and checks it as `lilbee engine install` does. Then it creates the draft release with the `GITHUB_TOKEN` of this repository. No other token or secret exists. Set `prerelease` to create the release as a prerelease in the same call.
6. The publish job then writes `engine-manifest.json` onto the draft, with `tools/write_pack_manifest.py` of lilbee, and publishes the release. If the job fails after it created the draft, delete the draft and use "Re-run failed jobs": it takes the same artifacts, with no new build, while the run keeps them.

## Use a batch in lilbee

The `engine-manifest` workflow of lilbee applies the manifests each day and opens a pull request with the new pack list.
