#!/usr/bin/env bash
# Refuse to deploy an image this repository's CI did not build.
#
#   .github/scripts/verify-image-provenance.sh <commit-sha>
#
# For each image in ECR, checks the signed SLSA build provenance attestation that the staging
# deployment created when it pushed the image (actions/attest): the signature must be valid
# (Sigstore), and it must have been made by this repository's deploy.yml in a run for the main
# branch. An image pushed to ECR any other way (a laptop, another repository) has no such
# attestation and is rejected, even though the deploy role could pull it.
#
# Needs AWS credentials, AWS_REGION, GH_TOKEN and GITHUB_REPOSITORY.
set -euo pipefail

tag="${1:?usage: $0 <commit-sha>}"
[[ "$tag" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Image tag must be a full 40-character commit SHA, got: $tag"; exit 1; }
: "${AWS_REGION:?AWS_REGION must be set}" "${GH_TOKEN:?GH_TOKEN must be set}" "${GITHUB_REPOSITORY:?}"

account=$(aws sts get-caller-identity --query Account --output text)
registry="$account.dkr.ecr.$AWS_REGION.amazonaws.com"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"

# gh reads the image manifest (for its digest) with Docker's registry credentials.
aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"

for component in backend frontend; do
  image="$registry/cloudforge-$component:$tag"
  # deploy.yml signs as a reusable workflow, so it is the signer to check (not ci.yml, its caller).
  if ! gh attestation verify "oci://$image" --repo "$GITHUB_REPOSITORY" \
      --signer-workflow "$GITHUB_REPOSITORY/.github/workflows/deploy.yml" \
      --source-ref refs/heads/main --format json >/dev/null; then
    echo "::error title=Unverified image::cloudforge-$component:$tag has no valid build provenance from $GITHUB_REPOSITORY (main). It was not built and pushed by this repository's CI; refusing to deploy it."
    exit 1
  fi
  echo "✅ cloudforge-$component:$tag: provenance verified ($GITHUB_REPOSITORY, refs/heads/main)"
  echo "| cloudforge-$component | \`$tag\` | ✅ provenance verified |" >>"$summary"
done
