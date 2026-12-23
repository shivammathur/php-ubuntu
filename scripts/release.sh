add_assets() {
  ls -laR ./builds
  for asset in ./builds/*/*; do
    if [[ ! "$(basename "$asset")" =~ ^php_[0-9]+\.[0-9]+(\.[0-9]+([[:alpha:]]+[0-9]+)?)?-(nts|zts)(-dbgsym)?\+ubuntu[0-9]{2}\.[0-9]{2}(_arm64(-minimal)?)?\.tar\.zst$ ]]; then
      echo "Invalid PHP cache filename: $asset" >&2
      return 1
    fi
    if [[ $asset == *_arm64-minimal.tar.zst ]]; then
      minimal_assets+=("$asset")
    else
      assets+=("$asset")
    fi
    if [[ ! "$(basename "$asset")" =~ [0-9]+\.[0-9]+\.[0-9]+ ]]; then
      mirror_assets+=("$asset")
    fi
  done
}

release_cds() {
  sudo cp ./scripts/cds /usr/local/bin/cds && sudo sed -i "s|REPO|$GITHUB_REPOSITORY|" /usr/local/bin/cds && sudo chmod a+x /usr/local/bin/cds
  if [[ "$GITHUB_MESSAGE" != *skip-cloudsmith* ]]; then
    printf '%s\0' "${cds_assets[@]}" | xargs -0 -n 1 -P 8 cds || return 1
  fi
}

install_awscli() {
  if ! command -v aws >/dev/null 2>&1; then
    pip3 install --upgrade awscli >/dev/null || return 1
  fi
  # Avoid CRT transfer timeouts with the S3-compatible mirrors.
  aws configure set s3.preferred_transfer_client classic || return 1
  aws configure set retry_mode standard || return 1
  aws configure set max_attempts 5
}

clear_cf_cache() {
  curl -sS -X POST "https://api.cloudflare.com/client/v4/zones/$CF_CACHE_ZONE/purge_cache" \
      -H "Authorization: Bearer $CF_CACHE_KEY" -H "Content-Type: application/json" \
      --data '{"tags":["php-ubuntu"]}'
}

upload_to_setup_php_s3() {
  echo "Uploading artifacts to setup-php S3"
  export AWS_ACCESS_KEY_ID="$SETUP_PHP_AWS_ACCESS_KEY_ID"
  export AWS_SECRET_ACCESS_KEY="$SETUP_PHP_AWS_SECRET_ACCESS_KEY"
  for asset in "$@"; do
    # This S3-compatible endpoint rejects optional multipart checksum headers.
    AWS_REQUEST_CHECKSUM_CALCULATION=when_required aws --endpoint-url "$SETUP_PHP_AWS_S3_ENDPOINT" s3 cp "$asset" "s3://php-ubuntu/$(basename "$asset")" --only-show-errors || return 1
  done
  clear_cf_cache
}

upload_to_cloudflare_r2_s3() {
  echo "Uploading artifacts to Cloudflare R2"
  export AWS_ACCESS_KEY_ID="$CF_R2_AWS_ACCESS_KEY_ID"
  export AWS_SECRET_ACCESS_KEY="$CF_R2_AWS_SECRET_ACCESS_KEY"
  for asset in "$@"; do
    aws --region auto --endpoint-url "$CF_R2_AWS_S3_ENDPOINT" s3 cp "$asset" "s3://php-ubuntu/$(basename "$asset")" --only-show-errors || return 1
  done
}

release_distribute() {
  install_awscli || return 1
  release_cds || return 1
  upload_to_setup_php_s3 "${mirror_assets[@]}" || return 1
  upload_to_cloudflare_r2_s3 "${mirror_assets[@]}" || return 1
}

release_upload() {
  local tag="$1" asset attempt
  shift
  [ "$#" -gt 0 ] || return 0
  # Another PHP version may create the release while this job is starting.
  gh release view "$tag" --json id >/dev/null ||
    gh release create "$tag" --latest=false -t "$tag" -n "$tag" ||
    gh release view "$tag" --json id >/dev/null || return 1
  for asset in "$@"; do
    for attempt in 1 2 3; do
      gh release upload "$tag" "$asset" --clobber && break
      [ "$attempt" -lt 3 ] || return 1
      sleep "$((attempt * 15))"
    done
  done
}

publish_installer() {
  mirror_assets=(./scripts/install.sh)
  cp ./scripts/install.sh ./scripts/php-ubuntu.sh || return 1
  cds_assets=(./scripts/php-ubuntu.sh)
  release_upload builds ./scripts/install.sh || return 1
  release_distribute || return 1
  gh release download builds -p build.log || return 1
  date '+%Y.%m.%d' >> build.log
  release_upload builds build.log
}

cd "$GITHUB_WORKSPACE" || exit 1
if [[ $INSTALLER_ONLY != true ]]; then
  assets=()
  minimal_assets=()
  mirror_assets=()
  rm -rf ./builds/zstd*
  add_assets || exit 1
  # Keep the two sets of versioned archives within GitHub's per-release limit.
  release_upload builds-minimal "${minimal_assets[@]}" || exit 1
  release_upload builds "${assets[@]}" || exit 1
  if (( ${#mirror_assets[@]} )); then
    cds_assets=("${mirror_assets[@]}")
    release_distribute || exit 1
  fi
fi

# Parallel version builds only write their own assets. Publish shared files
# once from the scheduled nightly build or the installer workflow.
if [[ $INSTALLER_ONLY == true || $GITHUB_EVENT_NAME == schedule ]]; then
  publish_installer || exit 1
fi
