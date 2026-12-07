#!/usr/bin/env bash

# shellcheck source=/dev/null
. /etc/os-release

if [ "${NIGHTLY:?}" = 'true' ] || [ "${BUILDS:-release}" = "debug" ] || [ "${TS:?}" = 'zts' ] || [ "$VERSION_ID" = "24.04" ] || [ "$VERSION_ID" = "26.04" ] || [[ "$PHP_VERSION" =~ ^8\.[2356]$ ]]; then
  echo php-builder;
else
  echo 'packages';
fi
