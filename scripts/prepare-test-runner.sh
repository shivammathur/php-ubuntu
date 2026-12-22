#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=/dev/null
. /etc/os-release
arch=$(dpkg --print-architecture)
source=$(PHP_VERSION="${1:?}" TS=nts NIGHTLY=false bash scripts/get-source.sh)
source=${source/packages/sury}

# The archives omit libraries already present on GitHub-hosted runners.
mapfile -t packages < "scripts/excluded.d/$source/ubuntu-$VERSION_ID-$arch"
packages+=(python3-apt systemd procps psmisc tzdata libc6-dev libavahi-client3)
case "$source-$VERSION_ID" in
  sury-22.04) packages+=(autoconf automake libssl-dev libtool media-types pkg-config shtool ucf) ;;
  php-builder-22.04) packages+=(libcups2 libpython3.10 libtirpc3) ;;
  php-builder-24.04) packages+=(shared-mime-info) ;;
  php-builder-26.04)
    packages+=(libxxhash-dev zlib1g-dev)
    if [[ $arch == amd64 ]]; then
      packages+=(libquadmath0)
    fi
    ;;
esac

# Install only missing prerequisites before the restore so the package checks
# still catch broken caches. Keep an existing HarfBuzz development package in
# sync with the version-locked libraries in the archive.
mapfile -t to_install < <(comm -23 \
  <(printf '%s\n' "${packages[@]}" | sort -u) \
  <(dpkg-query -W -f='${Package} ${db:Status-Status}\n' | awk '$2 == "installed" {print $1}' | sort -u))
if [[ $(dpkg-query -W -f='${db:Status-Status}' libharfbuzz-dev 2>/dev/null) == installed ]]; then
  to_install+=(libharfbuzz-dev)
fi
if [[ ${#to_install[@]} == 0 ]]; then
  exit 0
fi

sudo apt-get -o Acquire::Retries=2 update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 install -y \
  --no-install-recommends --no-remove "${to_install[@]}"
