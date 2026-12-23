#!/usr/bin/env bash

cp /var/lib/dpkg/status /var/lib/dpkg/status-orig
# php-builder assumes the GitHub Jammy AMD64 image already provides ODBC.
# Install after the snapshot so unixodbc-common accompanies libodbcinst2.
DEBIAN_FRONTEND=noninteractive apt-get install -y libblkid-dev libcurl4-openssl-dev libmount-dev libodbc2 libodbcinst2 libselinux1-dev || exit 1
curl -fsSL --retry 3 -o /tmp/install.sh "https://github.com/shivammathur/php-builder/releases/download/$PHP_VERSION/install.sh" || exit 1
bash /tmp/install.sh github "$PHP_VERSION" "${BUILDS:?}" "${TS:?}" || exit 1

# shellcheck source=/dev/null
. /etc/os-release
# shellcheck disable=SC1091
. ./scripts/packages.sh
if [ "$VERSION_ID" = '24.04' ] || [ "$VERSION_ID" = '26.04' ]; then
  purge_packages libbz2-dev libcairo2-dev libdav1d-dev libfontconfig-dev libfreetype-dev libgdk-pixbuf-2.0-dev libheif-dev libmagickcore-dev libmagickcore-6.q16-dev libwmf-dev libxpm-dev libxt-dev
  bash ./scripts/install-imagick-dependencies.sh || exit 1
fi
dev_only_packages=(
  libaom-dev
  libblkid-dev
  libcurl4-openssl-dev
  libdjvulibre-dev
  libevent-dev
  libgearman-dev
  libglib2.0-dev
  libimath-dev
  liblerc-dev
  libmcrypt-dev
  libmount-dev
  libopenexr-dev
  librdkafka-dev
  librrd-dev
  libselinux1-dev
  libsepol-dev
  libsm-dev
  libsmbclient-dev
  libvpx-dev
  libwebp-dev
  libx11-dev
  libx265-dev
  unixodbc-dev
)
purge_packages "${dev_only_packages[@]}"

if [[ $VERSION_ID == 22.04 && $BUILDS == debug && $TS == nts && $PHP_VERSION =~ ^(5\.6|7\.[0-4]|8\.[01])$ ]]; then
  bash ./scripts/register-debug-cache.sh "$PHP_VERSION" || exit 1
fi
