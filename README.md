# lilbee engine packs

Engine wheels for [lilbee](https://github.com/tobocop2/lilbee): llama.cpp, mistral.rs, text-embeddings-inference, ik_llama.cpp, mlx and OpenVINO Model Server.
Each release of this repository is one batch of wheels. A batch has its own tag. The publish job adds `engine-manifest.json` to the release, and only the `Update the engine index` workflow replaces it.

## Build a batch

1. Set `LILBEE_REF` to a tag of `tobocop2/lilbee`. The build uses `tools/wheel-build` and the pack tooling at that tag. A tag keeps its commit reachable. The run fails at once if the tag does not exist.
2. Run the `Build and publish engine packs` workflow. Pick an engine and give the batch a `tag_suffix` that no earlier tag has. The choice `all` selects every engine of `cells.yml`.
3. The plan skips each cell whose wheel a release already ships, so a run builds only the new cells. To build a published cell again, raise its build number in `cells.yml`.
4. The plan screens the licence that each cell declares with lilbee's own install check. If lilbee would refuse a cell, the run fails before any build starts.
5. The workflow builds each wheel and checks it as `lilbee engine install` does. Then it creates the release with the `GITHUB_TOKEN` of this repository. No other token or secret exists. Set `prerelease` to create the release as a prerelease in the same call.
6. The publish job then writes `engine-manifest.json` onto the batch release, with `tools/write_pack_manifest.py` of lilbee. It applies every published manifest to lilbee's record and uploads `engine_packs.json` to the release `engine-index`. An installed lilbee reads that list. If this step fails, run the `Update the engine index` workflow with the tag of the batch.

## Use a batch in lilbee

The `engine-manifest` workflow of lilbee applies the manifests each day and opens a pull request with the new pack list.
