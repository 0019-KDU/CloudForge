#!/usr/bin/env bash
# Push one commit's tested images to ECR: build once, never rebuild.
#
#   .github/scripts/ecr-push-images.sh <commit-sha> <image-artifact-dir>
#
# Loads the `docker save` tars that CI built, scanned and smoke-tested, and pushes them as
# <registry>/cloudforge-<component>:<commit-sha>. A tag that is already in ECR (a re-run) is not
# pushed again: the repositories have immutable tags.
#
# Writes the pushed image digests in `sha256sum` format to $RUNNER_TEMP/image-digests.txt, for the
# provenance attestation step (actions/attest, subject-checksums). The subject names leave out the
# registry host, so the AWS account ID is not published in the public transparency log.
#
# Needs AWS credentials (the GitHub OIDC deploy role) and AWS_REGION.
set -euo pipefail

tag="${1:?usage: $0 <commit-sha> <image-artifact-dir>}"
artifact_dir="${2:?usage: $0 <commit-sha> <image-artifact-dir>}"
[[ "$tag" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Image tag must be a full 40-character commit SHA, got: $tag"; exit 1; }
: "${AWS_REGION:?AWS_REGION must be set}"

components=(backend frontend)
account=$(aws sts get-caller-identity --query Account --output text)
registry="$account.dkr.ecr.$AWS_REGION.amazonaws.com"
digests="${RUNNER_TEMP:-/tmp}/image-digests.txt"
: >"$digests"

aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"

for component in "${components[@]}"; do
  repo="cloudforge-$component"
  if aws ecr describe-images --repository-name "$repo" --image-ids imageTag="$tag" >/dev/null 2>&1; then
    echo "$repo:$tag is already in ECR (re-run); tags are immutable, not pushing again."
  else
    tar="$artifact_dir/$component-image-$tag/image.tar"
    [[ -f "$tar" ]] || { echo "::error::Missing image artifact $tar"; exit 1; }
    docker load -i "$tar"
    docker tag "$repo:ci-$tag" "$registry/$repo:$tag"
    docker push "$registry/$repo:$tag"
  fi

  # The registry's manifest digest: what ECS pulls and what the attestation must name.
  digest=$(aws ecr describe-images --repository-name "$repo" --image-ids imageTag="$tag" \
    --query 'imageDetails[0].imageDigest' --output text)
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "::error::Unexpected digest for $repo:$tag: $digest"; exit 1; }
  echo "${digest#sha256:}  $repo" >>"$digests"
  echo "$repo:$tag → $digest"
done
