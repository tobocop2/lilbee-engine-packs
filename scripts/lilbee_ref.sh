#!/usr/bin/env bash
# Print the lilbee commit that LILBEE_REF_INPUT names, as lines for $GITHUB_OUTPUT:
#
#   bash scripts/lilbee_ref.sh
#
#   ref=<what to fetch: the commit, or refs/tags/<tag>>
#   tag=<the tag, or the commit when the input names no tag>
#   commit=<40-hex commit>
#
# LILBEE_REF_INPUT holds main, a tag name or a 40-hex commit. Unset or empty is main. The workflow sets it
# from its input lilbee_ref. main is the branch of lilbee, resolved to its commit at the time of the call,
# so a caller that needs one commit for several steps resolves once and passes the result on.
#
# A commit is its own ref, tag and commit, with no network call. The script fails when the name is not a
# tag name, when the tag does not exist, or when it does not resolve to a commit.
# An annotated tag lists its commit on the line that ends in ^{}; a lightweight
# tag lists the commit on its own line.
# LILBEE_REPO names the repository to ask; the default is the public one.

set -euo pipefail

repo="${LILBEE_REPO:-https://github.com/tobocop2/lilbee}"

fail() {  # message
  echo "lilbee_ref: $1" >&2
  exit 1
}

# White space around the value is dropped; white space inside it fails the name check.
name="${LILBEE_REF_INPUT:-}"
name="${name#"${name%%[![:space:]]*}"}"
name="${name%"${name##*[![:space:]]}"}"
name="${name:-main}"
[[ "${name}" =~ ^[A-Za-z0-9._-]+$ ]] || fail "the input lilbee_ref must hold main, one lilbee tag name or a commit"

if [[ "${name}" =~ ^[0-9a-f]{40}$ ]]; then
  printf 'ref=%s\ntag=%s\ncommit=%s\n' "${name}" "${name}" "${name}"
  exit 0
fi

if [ "${name}" = main ]; then
  lines="$(git ls-remote --exit-code --heads "${repo}" refs/heads/main)" || fail "the branch main of ${repo} cannot be read."
else
  lines="$(git ls-remote --exit-code --tags "${repo}" "refs/tags/${name}" "refs/tags/${name}^{}")" \
    || fail "the lilbee tag ${name} named in the input lilbee_ref does not exist. Create the tag on the lilbee commit to build from, or name another tag."
fi

sha="$(awk '/\^\{\}$/ { peeled = $1 } NR == 1 { first = $1 } END { print (peeled != "" ? peeled : first) }' <<< "${lines}")"
[[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || fail "the lilbee ref ${name} does not resolve to a commit."

if [ "${name}" = main ]; then
  printf 'ref=%s\ntag=%s\ncommit=%s\n' "${sha}" "${sha}" "${sha}"
else
  printf 'ref=refs/tags/%s\ntag=%s\ncommit=%s\n' "${name}" "${name}" "${sha}"
fi
